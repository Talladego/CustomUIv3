if not CustomUI then
    CustomUI = {}
end

-- Developer diagnostics: client `d()`, LogLuaMessage DEBUG, and optional WARNING mirrors.
-- Set `CustomUI.DebugLogging = true` in-game (or via a tiny loader) to re-enable.
if CustomUI.DebugLogging == nil then
    CustomUI.DebugLogging = false
end

-- OnUpdate invocation counters (no os.clock in-game). Default off; /cui perf on to enable.
if CustomUI.PerfDebug == nil then
    CustomUI.PerfDebug = false
end

CustomUI.PerfCounters = CustomUI.PerfCounters or
{
    total = {},
    frame = {},
    maxFrame = {},
    elapsed = 0,
}

-- Optional LibPerf hitch breadcrumbs; control via /libperf CustomUI …
-- (CustomUI.Perf was previously the call-counter table; that lives in PerfCounters now.)
if LibPerf and type(LibPerf.Scope) == "function" then
    local Perf = LibPerf.Scope("CustomUI")
    -- Do not raise a saved /libperf threshold. LibPerf persists it; a 250ms
    -- floor here overwrote a lower saved threshold on every reload.
    CustomUI.Perf = Perf
else
    CustomUI.Perf = {
        Begin = function() end,
        End = function() end,
        Mark = function() end,
    }
end

CustomUI.Name = "CustomUI"
-- Semver (MAJOR.MINOR.PATCH), matching RedAlert / ScenarioBalance / DungeonCoach.
-- One addon version for the whole modular package; components are toggles, not separately versioned releases.
CustomUI.Version = "1.4.28"
CustomUI.SlashCommands = CustomUI.SlashCommands or { "customui", "cui" }
CustomUI.Components = CustomUI.Components or {}
CustomUI.ComponentOrder = CustomUI.ComponentOrder or {}
CustomUI.Settings = CustomUI.Settings or { Components = {} }
-- Old saves can supply CustomUI.Settings without a Components table; RegisterComponent/Enable use it.
if type(CustomUI.Settings) == "table" and CustomUI.Settings.Components == nil then
    CustomUI.Settings.Components = {}
end
CustomUI.State = CustomUI.State or
{
    initialized = false,
    loadCount = 0,
    slashRegistered = false,
}

-- Chat prefix style matches StockPiler3 / WarTriage: colored [CustomUI] via LINK tag.
-- data=CUI: so a hyperlink hook can open settings (/cui). Stock data="0" is inert.
-- Keep LINK text ASCII only (see docs/api/lua-chat-strings.md).
local c_CHAT_PREFIX_TEXT = "CustomUI"
local c_CHAT_PREFIX_COLOR = { 255, 198, 80 }
local c_CHAT_LINK_DATA = "CUI:"
local c_CHAT_LINK_TAG = L"CUI:"
-- Stock chat checkbox icons (WarTriage / EZGuard). Prefer zero-padded IDs — short
-- `<icon57>` on LINK-prefixed System lines can render as mangled `@con57>` / `con57>`.
local c_ICON_ENABLED  = L"<icon00057>"
local c_ICON_DISABLED = L"<icon00058>"

local m_prevOnHyperLinkLButtonUp = nil
local m_chatLinkHooked = false

CustomUI.FollowLeader = CustomUI.FollowLeader or
{
    macroName = "CustomUI Follow Leader",
    macroIcon = 49,
    leaderName = L"",
    trackedSlots = {},
    fullSlotsWarned = false,
    handlersRegistered = false,
}

local m_stockActionButtonOnLButtonUp = nil
local g_followActionButtonOnLButtonUpWrapper = nil
local m_followLeaderHookActive = false

-- Controller / View (per component under Source/Components/<Name>/):
--   Controller: owns state, RegisterComponent, lifecycle (Initialize, Enable, Disable, Shutdown),
--   engine event/hook registration, and coordination with Shared/. Call View helpers when present.
--   View: optional View/<Name>.lua for labels, tooltips, and other presentation-only code; XML
--   event targets may live in View or (for stock-frame-heavy components) on the same namespace
--   from the controller when no View lua exists. See README.md and .cursor/rules/customui.mdc.
--   Load order: list Controller/*.lua before View/*.xml in CustomUI.mod; do not re-<Script> the
--   same *Controller.lua inside that template (PlayerStatusWindow.xml is the exception: it loads
--   only View/PlayerStatusWindow.lua after the mod already loaded the controller).
--   Root window instances: first step of CustomUI.Initialize (EnsureRootWindowInstances); .mod
--   lists files only—no <CreateWindow> in the manifest.
--
-- Settings UI: Source/SettingsWindow/ (window CustomUISettingsWindowTabbed), opened via /cui.
-- Removed legacy paths: CustomUI.SettingsWindow / MiniSettingsWindow, old Source/Settings broker,
--   in-addon View/*Tab.xml, and CustomUI.<Name>.Tab. Add tabs under Source/SettingsWindow/ only.

function CustomUI.ShowSettings()
    if DoesWindowExist("CustomUISettingsWindowTabbed") then
        WindowUtils.ToggleShowing("CustomUISettingsWindowTabbed")
    elseif CustomUI.PrintMessage then
        CustomUI.PrintMessage(L"Settings window is not available.")
    end
end

local function CallComponentHandler(component, handlerName)
    local handler = component and component[handlerName]

    if type(handler) == "function" then
        local result = handler(component)
        -- Handlers that do not return a value are treated as success.
        return result ~= false
    end

    return true
end

local function CountRegisteredComponents()
    return #CustomUI.ComponentOrder
end

local function NormalizeComponentName(componentName)
    if type(componentName) ~= "string" then
        return nil
    end

    local trimmedName = componentName:match("^%s*(.-)%s*$")

    if trimmedName == "" then
        return nil
    end

    local loweredName = string.lower(trimmedName)

    if loweredName == "hostiletargetwindow" or loweredName == "friendlytargetwindow" then
        loweredName = "targetwindow"
    end

    for _, registeredName in ipairs(CustomUI.ComponentOrder) do
        if string.lower(registeredName) == loweredName then
            return registeredName
        end
    end

    if loweredName == "targetwindow" then
        return "TargetWindow"
    end

    return trimmedName
end

local function ResolveTargetWindowDefaultEnabled(defaultEnabled)
    if defaultEnabled == true then
        return true
    end

    if CustomUI.Settings.Components.TargetWindow ~= nil then
        return CustomUI.Settings.Components.TargetWindow == true
    end

    if CustomUI.Settings.Components.HostileTargetWindow == true
    or CustomUI.Settings.Components.FriendlyTargetWindow == true then
        return true
    end

    return false
end

local function ResetWindowToDefault(windowName)
    if type(windowName) ~= "string" or windowName == "" then
        return
    end

    if type(LayoutEditor) == "table"
    and type(LayoutEditor.Settings) == "table" then
        LayoutEditor.Settings[windowName] = nil

        if type(LayoutEditor.windowsList) == "table"
        and LayoutEditor.windowsList[windowName] ~= nil then
            local windowData = LayoutEditor.windowsList[windowName]
            windowData.isLocked = false

            if windowData.isDefaultHidden == true then
                LayoutEditor.UserHide(windowName)
            else
                LayoutEditor.UserShow(windowName)
            end
        end
    end

    if DoesWindowExist(windowName) then
        WindowRestoreDefaultSettings(windowName)
    end
end

--- True when LayoutEditor has the window marked user-hidden (Hidden column).
local function LayoutEditorIsUserHidden(windowName)
    if type(LayoutEditor) ~= "table" or type(LayoutEditor.windowsList) ~= "table" then
        return false
    end
    local data = LayoutEditor.windowsList[windowName]
    return data ~= nil and data.isUserHidden == true
end

--- Hide a stock window while a CustomUI replacement is active.
--- tracked[windowName] = true  → we hid it (safe to UserShow on restore)
--- tracked[windowName] = false → already user-hidden (leave hidden on restore)
--- Call once per enable-cycle per window; later calls only re-assert hide.
local function HideStockForReplace(windowName, tracked)
    if type(tracked) ~= "table" or type(windowName) ~= "string" or windowName == "" then
        return
    end
    if type(LayoutEditor) ~= "table" or type(LayoutEditor.windowsList) ~= "table" then
        if DoesWindowExist(windowName) then
            WindowSetShowing(windowName, false)
        end
        return
    end
    if LayoutEditor.windowsList[windowName] == nil then
        if DoesWindowExist(windowName) then
            WindowSetShowing(windowName, false)
        end
        return
    end

    if tracked[windowName] ~= nil then
        if tracked[windowName] == true and not LayoutEditorIsUserHidden(windowName) then
            LayoutEditor.UserHide(windowName)
        end
        return
    end

    if LayoutEditorIsUserHidden(windowName) then
        tracked[windowName] = false
        return
    end

    LayoutEditor.UserHide(windowName)
    tracked[windowName] = true
end

--- Restore stock after CustomUI replace ends. Only UserShow if we hid it.
--- @return boolean true if the window was UserShown
local function RestoreStockAfterReplace(windowName, tracked)
    if type(tracked) ~= "table" or type(windowName) ~= "string" or windowName == "" then
        return false
    end
    local weHid = tracked[windowName]
    tracked[windowName] = nil
    if weHid ~= true then
        return false
    end
    if type(LayoutEditor) == "table"
        and type(LayoutEditor.windowsList) == "table"
        and LayoutEditor.windowsList[windowName] ~= nil
    then
        LayoutEditor.UserShow(windowName)
        return true
    elseif DoesWindowExist(windowName) then
        WindowSetShowing(windowName, true)
        return true
    end
    return false
end

local function RestoreAllStockAfterReplace(tracked)
    if type(tracked) ~= "table" then
        return
    end
    local names = {}
    for windowName in pairs(tracked) do
        names[#names + 1] = windowName
    end
    for i = 1, #names do
        RestoreStockAfterReplace(names[i], tracked)
    end
end

local function CountEnabledComponents()
    local enabledCount = 0

    for _, componentName in ipairs(CustomUI.ComponentOrder) do
        if CustomUI.IsComponentEnabled(componentName) then
            enabledCount = enabledCount + 1
        end
    end

    return enabledCount
end

function CustomUI.GetRegisteredComponentCount()
    return CountRegisteredComponents()
end

function CustomUI.GetEnabledComponentCount()
    return CountEnabledComponents()
end

function CustomUI.GetComponentStatusText()
    local registeredCount = CountRegisteredComponents()
    local enabledCount = CountEnabledComponents()

    if registeredCount == 0 then
        return L"components: none registered"
    end

    return L"components: " .. towstring(enabledCount) .. L"/" .. towstring(registeredCount) .. L" enabled"
end

-- StockPiler3-style: [CustomUI] with LINK color + clickable data=CUI:, then message body.
local function GetChatPrefixWString(includeSpace)
    local coloredPartRaw = string.format(
        "<LINK data=\"%s\" color=\"%d,%d,%d\" text=\"%s\">",
        c_CHAT_LINK_DATA,
        c_CHAT_PREFIX_COLOR[1],
        c_CHAT_PREFIX_COLOR[2],
        c_CHAT_PREFIX_COLOR[3],
        c_CHAT_PREFIX_TEXT
    )
    local prefix = L"[" .. towstring(coloredPartRaw) .. L"]"
    if includeSpace then
        prefix = prefix .. L" "
    end
    return prefix
end

local function IsCustomUIChatLink(linkData)
    if linkData == nil or type(wstring) ~= "table" or type(wstring.gsub) ~= "function" then
        return false
    end
    local data = linkData
    if type(data) ~= "wstring" then
        data = towstring(tostring(data))
    end
    local _, findCount = wstring.gsub(data, c_CHAT_LINK_TAG, L"")
    return (tonumber(findCount) or 0) > 0
end

local function OnCustomUIHyperLinkLButtonUp(linkData, flags, x, y)
    if IsCustomUIChatLink(linkData) then
        CustomUI.ShowSettings()
        return
    end
    if m_prevOnHyperLinkLButtonUp then
        m_prevOnHyperLinkLButtonUp(linkData, flags, x, y)
    end
end

--- Hook chat hyperlinks so clicking [CustomUI] opens settings (/cui).
function CustomUI.InstallChatLinkHook()
    if m_chatLinkHooked then
        return
    end
    if type(EA_ChatWindow) ~= "table" or type(EA_ChatWindow.OnHyperLinkLButtonUp) ~= "function" then
        return
    end
    m_prevOnHyperLinkLButtonUp = EA_ChatWindow.OnHyperLinkLButtonUp
    EA_ChatWindow.OnHyperLinkLButtonUp = OnCustomUIHyperLinkLButtonUp
    m_chatLinkHooked = true
end

function CustomUI.UninstallChatLinkHook()
    if not m_chatLinkHooked then
        return
    end
    -- Only restore if our wrapper is still installed (FollowLeader pattern; #26).
    if type(EA_ChatWindow) == "table"
        and EA_ChatWindow.OnHyperLinkLButtonUp == OnCustomUIHyperLinkLButtonUp
        and m_prevOnHyperLinkLButtonUp ~= nil
    then
        EA_ChatWindow.OnHyperLinkLButtonUp = m_prevOnHyperLinkLButtonUp
    end
    m_prevOnHyperLinkLButtonUp = nil
    m_chatLinkHooked = false
end

function CustomUI.PrintMessage(message)
    if type(message) == "string" then
        message = towstring(message)
    end

    if type(message) ~= "wstring" and type(message) ~= "string" then
        return
    end

    local output = GetChatPrefixWString(true) .. message

    if EA_ChatWindow and EA_ChatWindow.Print then
        EA_ChatWindow.Print(output, SystemData.SystemLogFilters.GENERAL)
        return
    end

    TextLogAddEntry("System", SystemData.SystemLogFilters.GENERAL, output)
end

--- Optional client debug hook (`d`). Do not assign global `d` from addons; read-only via this accessor (README).
function CustomUI.GetClientDebugLog()
    return rawget(_G, "d")
end

--- SCT / diagnostic trace when `CustomUI.DebugLogging` is true: uses client `d()` if present, otherwise DEBUG `LogLuaMessage` (Low #16 — visible without `d`).
function CustomUI.SCTLog(message)
    if CustomUI.DebugLogging ~= true then
        return
    end
    if type(message) == "string" then
        message = towstring(message)
    end
    if type(message) ~= "wstring" and type(message) ~= "string" then
        return
    end
    local dfn = CustomUI.GetClientDebugLog()
    if type(dfn) == "function" then
        dfn(message)
        return
    end
    if LogLuaMessage and SystemData and SystemData.UiLogFilters then
        LogLuaMessage("Lua", SystemData.UiLogFilters.DEBUG, L"[CustomUI.SCT] " .. message)
    end
end

--- Log a protected-call failure. `filter` defaults to WARNING.
function CustomUI.LogProtectedCallFailure(context, err, filter)
    if not LogLuaMessage or not SystemData or not SystemData.UiLogFilters then
        return
    end

    filter = filter or SystemData.UiLogFilters.WARNING
    local msg = "[CustomUI] " .. tostring(context or "unknown") .. ": " .. tostring(err or "unknown error")
    if type(towstring) == "function" then
        LogLuaMessage("Lua", filter, towstring(msg))
    end
end

function CustomUI.TryCall(context, fn, ...)
    if type(fn) ~= "function" then
        CustomUI.LogProtectedCallFailure(context, "expected function, got " .. type(fn))
        return false
    end

    local results = { pcall(fn, ...) }
    local ok = table.remove(results, 1)
    if ok then
        if #results == 0 then
            return true
        end
        return true, unpack(results)
    end

    CustomUI.LogProtectedCallFailure(context, results[1])
    return false
end

--- For hot-path optional lookups: log only when `CustomUI.DebugLogging` is true.
function CustomUI.TryCallQuiet(context, fn, ...)
    if type(fn) ~= "function" then
        if CustomUI.DebugLogging == true then
            CustomUI.LogProtectedCallFailure(
                context,
                "expected function, got " .. type(fn),
                SystemData and SystemData.UiLogFilters and SystemData.UiLogFilters.DEBUG
            )
        end
        return false
    end

    local results = { pcall(fn, ...) }
    local ok = table.remove(results, 1)
    if ok then
        if #results == 0 then
            return true
        end
        return true, unpack(results)
    end

    if CustomUI.DebugLogging == true then
        CustomUI.LogProtectedCallFailure(
            context,
            results[1],
            SystemData and SystemData.UiLogFilters and SystemData.UiLogFilters.DEBUG
        )
    end
    return false
end

function CustomUI.NarrowWString(value)
    if value == nil then
        return ""
    end
    if type(value) == "string" then
        return value
    end
    if type(WStringToString) == "function" then
        local ok, narrowed = CustomUI.TryCallQuiet("NarrowWString", WStringToString, value)
        if ok and type(narrowed) == "string" and narrowed ~= "" then
            return narrowed
        end
    end
    return tostring(value) or ""
end

function CustomUI.PrintStatusMessage()
    local registeredCount = CountRegisteredComponents()
    local enabledCount = CountEnabledComponents()
    CustomUI.PrintMessage(
        L"v" .. towstring(CustomUI.Version)
            .. L" loaded. "
            .. towstring(enabledCount) .. L"/" .. towstring(registeredCount)
            .. L" components enabled. /cui opens settings."
    )
    CustomUI.PrintComponentStatuses()
end

function CustomUI.PrintComponentStatuses()
    if CountRegisteredComponents() == 0 then
        CustomUI.PrintMessage(L"No components registered.")
        return
    end

    for _, componentName in ipairs(CustomUI.ComponentOrder) do
        local icon = c_ICON_DISABLED
        if CustomUI.IsComponentEnabled(componentName) then
            icon = c_ICON_ENABLED
        end
        -- Plain ASCII prefix (no LINK) so `<icon…>` is not escaped/mangled on the same line.
        -- ScenarioBalance: icon tags must stay outside LINK/ColorText wrappers.
        local output = L"[CustomUI] --- " .. icon .. L" " .. towstring(componentName)
        if EA_ChatWindow and EA_ChatWindow.Print then
            EA_ChatWindow.Print(output, SystemData.SystemLogFilters.GENERAL)
        else
            TextLogAddEntry("System", SystemData.SystemLogFilters.GENERAL, output)
        end
    end
end

function CustomUI.PerfCount(key, amount)
    if CustomUI.PerfDebug ~= true or type(key) ~= "string" or key == "" then
        return
    end

    amount = tonumber(amount) or 1
    local perf = CustomUI.PerfCounters
    perf.total[key] = (perf.total[key] or 0) + amount
    perf.frame[key] = (perf.frame[key] or 0) + amount
end

function CustomUI.PerfEndFrame(elapsedTime)
    if CustomUI.PerfDebug ~= true then
        return
    end

    local elapsed = tonumber(elapsedTime) or 0
    if elapsed > 0 then
        CustomUI.PerfCounters.elapsed = (CustomUI.PerfCounters.elapsed or 0) + elapsed
    end

    local frameCounts = CustomUI.PerfCounters.frame
    local maxFrame = CustomUI.PerfCounters.maxFrame
    for key, count in pairs(frameCounts) do
        if count > (maxFrame[key] or 0) then
            maxFrame[key] = count
        end
    end

    CustomUI.PerfCounters.frame = {}
end

function CustomUI.PerfReset()
    CustomUI.PerfCounters.total = {}
    CustomUI.PerfCounters.frame = {}
    CustomUI.PerfCounters.maxFrame = {}
    CustomUI.PerfCounters.elapsed = 0
end

function CustomUI.PrintPerfReport()
    if CustomUI.PerfDebug ~= true then
        CustomUI.PrintMessage(L"PerfDebug is off. Use /cui perf on, then fight or idle, then /cui perf.")
        return
    end

    local keys = {
        "buffTrackerUpdate",
        "buffTrackerScaleWrites",
        "buffTrackerShowingWrites",
        "groupWindowTrackerUpdates",
    }

    local elapsed = tonumber(CustomUI.PerfCounters.elapsed) or 0
    CustomUI.PrintMessage(L"Perf counters (elapsed " .. towstring(string.format("%.1f", elapsed)) .. L"s):")
    for i = 1, #keys do
        local key = keys[i]
        local total = CustomUI.PerfCounters.total[key] or 0
        local maxFrame = CustomUI.PerfCounters.maxFrame[key] or 0
        CustomUI.PrintMessage(
            towstring(key) .. L": total=" .. towstring(total) .. L" max/frame=" .. towstring(maxFrame)
        )
    end
end

function CustomUI.PrintHelp()
    CustomUI.PrintMessage(L"Commands: /customui, /customui status, /customui components, /customui enable <name>, /customui disable <name>, /customui toggle <name>, /customui clear icon cache, /customui followmacro, /customui perf [on|off|reset], /customui help")
    CustomUI.PrintMessage(L"Hitch log: /libperf CustomUI on 250 (needs LibPerf; logs/libperf_CustomUI.log)")
end

local function NormalizePlayerName(nameValue)
    if nameValue == nil then
        return L""
    end

    local n = tostring(nameValue)
    local pos = string.find(n, "^", 1, true)
    if pos then
        n = string.sub(n, 1, pos - 1)
    end
    n = n:gsub("^%s+", ""):gsub("%s+$", "")
    return towstring(n)
end

local function BuildFollowLeaderMacroText(leaderName)
    return L"/follow"
end

local function GetMacroId(macroName)
    local macros = GetMacrosData and GetMacrosData() or {}
    local expected = towstring(macroName)
    for i = 1, #macros do
        if macros[i].name == expected then
            return i
        end
    end
    return nil
end

local function GetMacroSlots(macroId)
    local slots = {}
    if not macroId or not ActionBars or not ActionBars.m_Bars then
        return slots
    end
    for i = 1, #ActionBars.m_Bars do
        local bar = ActionBars.m_Bars[i]
        for j = 1, #(bar.m_Buttons or {}) do
            local b = bar.m_Buttons[j]
            if b and b.m_ActionType == GameData.PlayerActions.DO_MACRO and b.m_ActionId == macroId then
                slots[#slots + 1] = b.m_HotBarSlot
            end
        end
    end
    return slots
end

local function InstallFollowLeaderActionHook()
    -- Already wrapped (including orphaned pass-through after a later addon wrapped).
    if m_stockActionButtonOnLButtonUp ~= nil and g_followActionButtonOnLButtonUpWrapper ~= nil then
        m_followLeaderHookActive = true
        return
    end
    if type(ActionButton) ~= "table" or type(ActionButton.OnLButtonUp) ~= "function" then
        return
    end

    m_stockActionButtonOnLButtonUp = ActionButton.OnLButtonUp
    g_followActionButtonOnLButtonUpWrapper = function(self, flags, x, y)
        local nextFn = m_stockActionButtonOnLButtonUp
        if not m_followLeaderHookActive then
            -- Truthiness only (no type()): keep "field reads then tail call" literal
            -- for foreign hotbar clicks — /assist macros are sensitive here.
            if nextFn then
                return nextFn(self, flags, x, y)
            end
            return
        end

        -- Field reads only, then a tail call: the client drops /assist from a
        -- hotbar macro if addon code calls a Lua function while the click is
        -- handled.
        if not self
            or self.m_ActionType ~= GameData.PlayerActions.DO_MACRO
            or self.m_ActionId ~= CustomUI.FollowLeader.macroId
            or Cursor.Data ~= nil
        then
            if nextFn then
                return nextFn(self, flags, x, y)
            end
            return
        end

        local ok, r1, r2, r3, r4, r5 = CustomUI.TryCall(
            "ActionButton.OnLButtonUp",
            nextFn,
            self,
            flags,
            x,
            y
        )

        SendChatText(L"/follow ", L"")

        if not ok then
            return
        end

        return r1, r2, r3, r4, r5
    end

    m_followLeaderHookActive = true
    ActionButton.OnLButtonUp = g_followActionButtonOnLButtonUpWrapper
end

local function RestoreFollowLeaderActionHook()
    m_followLeaderHookActive = false
    if m_stockActionButtonOnLButtonUp == nil then
        return
    end

    -- Only restore if our wrapper is still installed. If a later addon wrapped
    -- on top, leave ours as a pass-through and keep the captured original so
    -- the orphaned closure does not nil-call.
    if type(ActionButton) == "table" and ActionButton.OnLButtonUp == g_followActionButtonOnLButtonUpWrapper then
        ActionButton.OnLButtonUp = m_stockActionButtonOnLButtonUp
        g_followActionButtonOnLButtonUpWrapper = nil
        m_stockActionButtonOnLButtonUp = nil
    end
end

local function ApplyFollowLeaderActionToMacroSlots(macroName, leaderName)
    local macroId = GetMacroId(macroName)
    CustomUI.FollowLeader.macroId = macroId
    if not macroId then
        CustomUI.FollowLeader.trackedSlots = {}
        return
    end
    if not ActionBars or type(ActionBars.BarAndButtonIdFromSlot) ~= "function" then
        return
    end
    local slots = GetMacroSlots(macroId)
    if #slots > 0 then
        CustomUI.FollowLeader.trackedSlots = slots
    else
        slots = CustomUI.FollowLeader.trackedSlots or {}
    end
    for i = 1, #slots do
        local hbar, buttonId = ActionBars:BarAndButtonIdFromSlot(slots[i])
        local button = hbar and hbar.m_Buttons and hbar.m_Buttons[buttonId]
        if button and button.m_Name then
            local actionWindow = button.m_Name .. "Action"
            if leaderName ~= nil and leaderName ~= L"" then
                WindowSetGameActionData(actionWindow, GameData.PlayerActions.SET_TARGET, 0, leaderName)
            else
                WindowSetGameActionData(actionWindow, GameData.PlayerActions.DO_MACRO, macroId, L"")
            end
        end
    end
end

local function ResolveCurrentLeaderName()
    local playerName = NormalizePlayerName(GameData and GameData.Player and GameData.Player.name)

    if IsWarBandActive and IsWarBandActive() and not (GameData and GameData.Player and GameData.Player.isInScenario) then
        local info = PartyUtils and PartyUtils.GetWarbandLeader and PartyUtils.GetWarbandLeader()
        local wbLeaderName = NormalizePlayerName(info and info.name)
        if wbLeaderName ~= L"" and wbLeaderName ~= playerName then
            return wbLeaderName
        end
        return L""
    end

    local partyData = PartyUtils and PartyUtils.GetPartyData and PartyUtils.GetPartyData() or {}
    for _, memberData in ipairs(partyData) do
        if memberData and memberData.isGroupLeader and memberData.name then
            local partyLeaderName = NormalizePlayerName(memberData.name)
            if partyLeaderName ~= L"" and partyLeaderName ~= playerName then
                return partyLeaderName
            end
        end
    end

    return L""
end

local function UpdateMacroDefinition(macroName, macroText, macroIcon)
    if type(GetMacrosData) ~= "function" or type(SetMacroData) ~= "function" then
        return false
    end

    local macros = GetMacrosData() or {}
    local targetName = towstring(macroName)
    local macroSlot = nil

    for i = 1, #macros do
        local row = macros[i]
        if row.name == targetName then
            macroSlot = i
            break
        elseif row.iconNum == 0 and macroSlot == nil then
            macroSlot = i
        end
    end

    if macroSlot ~= nil then
        SetMacroData(targetName, macroText, macroIcon, macroSlot)
        CustomUI.FollowLeader.fullSlotsWarned = false
        return true
    end

    if not CustomUI.FollowLeader.fullSlotsWarned then
        CustomUI.PrintMessage(L"Could not create Follow Leader macro because all macro slots are full.")
        CustomUI.FollowLeader.fullSlotsWarned = true
    end
    return false
end

function CustomUI.RefreshFollowLeaderMacro()
    local leaderName = ResolveCurrentLeaderName()
    CustomUI.FollowLeader.leaderName = leaderName
    local text = BuildFollowLeaderMacroText(leaderName)
    UpdateMacroDefinition(CustomUI.FollowLeader.macroName, text, CustomUI.FollowLeader.macroIcon)
    ApplyFollowLeaderActionToMacroSlots(CustomUI.FollowLeader.macroName, leaderName)
end

function CustomUI.OnFollowLeaderStateChanged()
    CustomUI.RefreshFollowLeaderMacro()
end

function CustomUI.OnFollowLeaderMacrosChanged()
    CustomUI.FollowLeader.macroId = GetMacroId(CustomUI.FollowLeader.macroName)
end

function CustomUI.RegisterFollowLeaderHandlers()
    if CustomUI.FollowLeader.handlersRegistered then
        return
    end

    RegisterEventHandler(SystemData.Events.GROUP_SET_LEADER,                   "CustomUI.OnFollowLeaderStateChanged")
    RegisterEventHandler(SystemData.Events.GROUP_PLAYER_ADDED,                 "CustomUI.OnFollowLeaderStateChanged")
    RegisterEventHandler(SystemData.Events.PLAYER_GROUP_LEADER_STATUS_UPDATED, "CustomUI.OnFollowLeaderStateChanged")
    RegisterEventHandler(SystemData.Events.GROUP_ACCEPT_INVITATION,            "CustomUI.OnFollowLeaderStateChanged")
    RegisterEventHandler(SystemData.Events.BATTLEGROUP_ACCEPT_INVITATION,      "CustomUI.OnFollowLeaderStateChanged")
    RegisterEventHandler(SystemData.Events.GROUP_SETTINGS_UPDATED,             "CustomUI.OnFollowLeaderStateChanged")
    RegisterEventHandler(SystemData.Events.GROUP_LEAVE,                        "CustomUI.OnFollowLeaderStateChanged")
    RegisterEventHandler(SystemData.Events.BATTLEGROUP_UPDATED,                "CustomUI.OnFollowLeaderStateChanged")
    RegisterEventHandler(SystemData.Events.MACROS_LOADED,                      "CustomUI.OnFollowLeaderMacrosChanged")
    RegisterEventHandler(SystemData.Events.MACRO_UPDATED,                      "CustomUI.OnFollowLeaderMacrosChanged")

    InstallFollowLeaderActionHook()

    CustomUI.FollowLeader.handlersRegistered = true
end

function CustomUI.UnregisterFollowLeaderHandlers()
    if not CustomUI.FollowLeader.handlersRegistered then
        return
    end

    UnregisterEventHandler(SystemData.Events.GROUP_SET_LEADER,                   "CustomUI.OnFollowLeaderStateChanged")
    UnregisterEventHandler(SystemData.Events.GROUP_PLAYER_ADDED,                 "CustomUI.OnFollowLeaderStateChanged")
    UnregisterEventHandler(SystemData.Events.PLAYER_GROUP_LEADER_STATUS_UPDATED, "CustomUI.OnFollowLeaderStateChanged")
    UnregisterEventHandler(SystemData.Events.GROUP_ACCEPT_INVITATION,            "CustomUI.OnFollowLeaderStateChanged")
    UnregisterEventHandler(SystemData.Events.BATTLEGROUP_ACCEPT_INVITATION,      "CustomUI.OnFollowLeaderStateChanged")
    UnregisterEventHandler(SystemData.Events.GROUP_SETTINGS_UPDATED,             "CustomUI.OnFollowLeaderStateChanged")
    UnregisterEventHandler(SystemData.Events.GROUP_LEAVE,                        "CustomUI.OnFollowLeaderStateChanged")
    UnregisterEventHandler(SystemData.Events.BATTLEGROUP_UPDATED,                "CustomUI.OnFollowLeaderStateChanged")
    UnregisterEventHandler(SystemData.Events.MACROS_LOADED,                      "CustomUI.OnFollowLeaderMacrosChanged")
    UnregisterEventHandler(SystemData.Events.MACRO_UPDATED,                      "CustomUI.OnFollowLeaderMacrosChanged")

    RestoreFollowLeaderActionHook()

    CustomUI.FollowLeader.handlersRegistered = false
end

function CustomUI.RegisterSlashCommands()
    if CustomUI.State.slashRegistered or LibSlash == nil then
        return
    end

    for _, slashCommand in ipairs(CustomUI.SlashCommands) do
        LibSlash.RegisterSlashCmd(slashCommand, CustomUI.HandleSlashCommand)
    end

    CustomUI.State.slashRegistered = true
end

function CustomUI.UnregisterSlashCommands()
    if not CustomUI.State.slashRegistered or LibSlash == nil then
        return
    end

    for _, slashCommand in ipairs(CustomUI.SlashCommands) do
        LibSlash.UnregisterSlashCmd(slashCommand)
    end

    CustomUI.State.slashRegistered = false
end

function CustomUI.HandleSlashCommand(input)
    local command = "status"
    local argument = nil
    local trimmedInput = ""

    if type(input) == "string" then
        trimmedInput = input:match("^%s*(.-)%s*$")

        if trimmedInput ~= "" then
            local parsedCommand, parsedArgument = trimmedInput:match("^(%S+)%s*(.-)$")
            command = string.lower(parsedCommand or command)
            argument = parsedArgument
        end
    end

    if trimmedInput == "" then
        CustomUI.ShowSettings()
        CustomUI.PrintHelp()
        return
    end

    if trimmedInput == "mini" then
        if CustomUI.PrintMessage then
            CustomUI.PrintMessage(L"Open /cui for CustomUI settings.")
        end
        return
    end

    if command == "status" then
        CustomUI.PrintStatusMessage()
        return
    end

    if command == "components" then
        CustomUI.PrintComponentStatuses()
        return
    end

    if command == "help" then
        CustomUI.PrintHelp()
        return
    end

    if command == "perf" then
        local arg = string.lower(string.gsub((argument or ""):match("^%s*(.-)%s*$") or "", "%s+", " "))
        if arg == "on" then
            CustomUI.PerfDebug = true
            CustomUI.PerfReset()
            CustomUI.PrintMessage(L"PerfDebug enabled; counters reset.")
            return
        end
        if arg == "off" then
            CustomUI.PerfDebug = false
            CustomUI.PrintMessage(L"PerfDebug disabled.")
            return
        end
        if arg == "reset" then
            CustomUI.PerfReset()
            CustomUI.PrintMessage(L"Perf counters reset.")
            return
        end
        CustomUI.PrintPerfReport()
        return
    end

    if command == "followmacro" then
        CustomUI.RefreshFollowLeaderMacro()
        if CustomUI.FollowLeader.leaderName ~= L"" then
            CustomUI.PrintMessage(L"Follow Leader macro updated for: " .. CustomUI.FollowLeader.leaderName)
        else
            CustomUI.PrintMessage(L"Follow Leader macro updated (no party/warband leader detected; follows current target).")
        end
        return
    end

    if command == "clear" then
        local arg = string.lower(string.gsub((argument or ""):match("^%s*(.-)%s*$") or "", "%s+", " "))
        if arg == "icon cache" then
            if CustomUI.SCT and type(CustomUI.SCT.AbilityIconCacheClearAll) == "function" then
                CustomUI.SCT.AbilityIconCacheClearAll()
                CustomUI.PrintMessage(L"SCT ability icon cache cleared (session + saved hints).")
            else
                CustomUI.PrintMessage(L"SCT module not loaded; icon cache not cleared.")
            end
            return
        end
    end

    if command == "enable" or command == "disable" or command == "toggle" then
        local componentName = NormalizeComponentName(argument)

        if not componentName or not CustomUI.GetComponent(componentName) then
            CustomUI.PrintMessage(L"Unknown component: " .. towstring(argument or ""))
            return
        end

        local success = false

        if command == "enable" then
            success = CustomUI.EnableComponent(componentName)
        elseif command == "disable" then
            success = CustomUI.DisableComponent(componentName)
        else
            success = CustomUI.ToggleComponent(componentName)
        end

        if success then
            local stateText = L"disabled"

            if CustomUI.IsComponentEnabled(componentName) then
                stateText = L"enabled"
            end

            CustomUI.PrintMessage(towstring(componentName) .. L": " .. stateText)

        else
            CustomUI.PrintMessage(L"Unable to update component: " .. towstring(componentName))
        end

        return
    end

    CustomUI.PrintHelp()
end

function CustomUI.RegisterComponent(componentName, componentTable)
    if type(componentName) ~= "string" or componentName == "" then
        return nil
    end

    if type(componentTable) ~= "table" then
        componentTable = {}
    end

    componentTable.Name = componentName
    componentTable.Initialized = componentTable.Initialized or false
    componentTable.Enabled = componentTable.Enabled or false
    componentTable.DefaultEnabled = componentTable.DefaultEnabled ~= false

    if componentName == "TargetWindow" and CustomUI.Settings.Components[componentName] == nil then
        CustomUI.Settings.Components[componentName] = ResolveTargetWindowDefaultEnabled(componentTable.DefaultEnabled)
        CustomUI.Settings.Components.HostileTargetWindow = nil
        CustomUI.Settings.Components.FriendlyTargetWindow = nil
    elseif CustomUI.Settings.Components[componentName] == nil then
        CustomUI.Settings.Components[componentName] = componentTable.DefaultEnabled
    end

    CustomUI.Components[componentName] = componentTable

    local existsInOrder = false

    for _, registeredName in ipairs(CustomUI.ComponentOrder) do
        if registeredName == componentName then
            existsInOrder = true
            break
        end
    end

    if not existsInOrder then
        table.insert(CustomUI.ComponentOrder, componentName)
    end

    if CustomUI.State.initialized and not componentTable.Initialized then
        CustomUI.InitializeComponent(componentName)

        if CustomUI.IsComponentEnabled(componentName) then
            CustomUI.EnableComponent(componentName)
        end
    end

    return componentTable
end

function CustomUI.GetComponent(componentName)
    return CustomUI.Components[componentName]
end

function CustomUI.IsComponentEnabled(componentName)
    return CustomUI.Settings.Components[componentName] == true
end

function CustomUI.InitializeComponent(componentName)
    local component = CustomUI.Components[componentName]

    if not component or component.Initialized then
        return
    end

    local ok = CallComponentHandler(component, "Initialize")

    if ok then
        component.Initialized = true
    end
end

function CustomUI.EnableComponent(componentName)
    local component = CustomUI.Components[componentName]

    if not component then
        return false
    end

    if not component.Initialized then
        CustomUI.InitializeComponent(componentName)
        if not component.Initialized then
            return false
        end
    end

    if component.Enabled then
        return true
    end

    if CallComponentHandler(component, "Enable") then
        component.Enabled = true
        CustomUI.Settings.Components[componentName] = true
        return true
    end

    return false
end

function CustomUI.DisableComponent(componentName)
    local component = CustomUI.Components[componentName]

    if not component then
        return false
    end

    if component.Initialized then
        local disabled = CallComponentHandler(component, "Disable")
        if not disabled then
            return false
        end
        component.Enabled = false
    end

    CustomUI.Settings.Components[componentName] = false
    return true
end

function CustomUI.SetComponentEnabled(componentName, isEnabled)
    if isEnabled then
        return CustomUI.EnableComponent(componentName)
    end

    return CustomUI.DisableComponent(componentName)
end

function CustomUI.ToggleComponent(componentName)
    return CustomUI.SetComponentEnabled(componentName, not CustomUI.IsComponentEnabled(componentName))
end

function CustomUI.ResetWindowToDefault(windowName)
    ResetWindowToDefault(windowName)
end

function CustomUI.LayoutEditorIsUserHidden(windowName)
    return LayoutEditorIsUserHidden(windowName)
end

function CustomUI.HideStockForReplace(windowName, tracked)
    HideStockForReplace(windowName, tracked)
end

function CustomUI.RestoreStockAfterReplace(windowName, tracked)
    return RestoreStockAfterReplace(windowName, tracked)
end

function CustomUI.RestoreAllStockAfterReplace(tracked)
    RestoreAllStockAfterReplace(tracked)
end

function CustomUI.ResetAllToDefaults()
    for _, componentName in ipairs(CustomUI.ComponentOrder) do
        local component = CustomUI.Components[componentName]
        CallComponentHandler(component, "ResetToDefaults")
    end

    for _, componentName in ipairs(CustomUI.ComponentOrder) do
        local component = CustomUI.Components[componentName]
        local defaultEnabled = component ~= nil and component.DefaultEnabled == true
        CustomUI.Settings.Components[componentName] = defaultEnabled
        CustomUI.SetComponentEnabled(componentName, defaultEnabled)
    end

    return true
end

function CustomUI.InitializeComponents()
    -- Initialize every component (even when disabled) so LayoutEditor.RegisterWindow /
    -- UserHide run for movable roots. Then enable only the components that are on.
    for _, componentName in ipairs(CustomUI.ComponentOrder) do
        CustomUI.InitializeComponent(componentName)
    end

    for _, componentName in ipairs(CustomUI.ComponentOrder) do
        if CustomUI.IsComponentEnabled(componentName) then
            CustomUI.EnableComponent(componentName)
        end
    end
end

function CustomUI.ShutdownComponents()
    for _, componentName in ipairs(CustomUI.ComponentOrder) do
        local component = CustomUI.Components[componentName]

        if component then
            if component.Enabled then
                CallComponentHandler(component, "Disable")
                component.Enabled = false
            end

            if component.Initialized then
                CallComponentHandler(component, "Shutdown")
                component.Initialized = false
            end
        end
    end
end

-- Top-level window names from View/*.xml loaded by CustomUI.mod. We instantiate them with
-- CreateWindow (same as the former <CreateWindow> list in the .mod) at the first step of
-- CustomUI.Initialize, after all <File> scripts and templates are available but before
-- any component's Initialize runs. This keeps the mod manifest as files only and still
-- guarantees instances exist for disabled components (which never run Initialize) so
-- saved layout, DoesWindowExist, and the layout editor can resolve window names.
local ROOT_WINDOW_NAMES = {
    "CustomUIPlayerStatusWindow",
    "CustomUIPlayerPetWindow",
    "CustomUIHostileTargetWindow",
    "CustomUIFriendlyTargetWindow",
    "CustomUIHostileTargetHUD",
    "CustomUIFriendlyTargetHUD",
    "CustomUITargetAggroAlert",
    "CustomUIGroupWindow",
    -- UnitFrames groups before Root: Root OnInitialize calls UnitFrames.InitializeWindow and
    -- needs Group1–6 to exist for LayoutEditor.RegisterWindow.
    "CustomUIUnitFramesGroup1Window",
    "CustomUIUnitFramesGroup2Window",
    "CustomUIUnitFramesGroup3Window",
    "CustomUIUnitFramesGroup4Window",
    "CustomUIUnitFramesGroup5Window",
    "CustomUIUnitFramesGroup6Window",
    "CustomUIUnitFramesRoot",
    "CustomUISCTWindow", -- SCT root placeholder; was not in the old .mod list
    "CustomUIGroupIconsWorldProbe",
    "CustomUIGroupIconsDriver",
    "CustomUIKillTrackerWindow",
    "CustomUIKillTrackerScoreWindow",
    "CustomUIQoLDriver",
    "CustomUIQoLTravelWindow",
    "CustomUIMacroWindow",
    "CustomUIMacroIconSelectionWindow",
    "CustomUIGlobalUpdateDriver",
}

local originalUpdateFromClient = nil
local g_updateFromClientWrapper = nil

local function ChildDidWork(result)
    return result == true
end

function CustomUI.OnGlobalUpdate(timePassed)
    CustomUI.PerfEndFrame(timePassed)
    CustomUI.TargetUpdateFlag = false
    local didWork = false
    if type(CustomUI.TargetPresence) == "table"
        and type(CustomUI.TargetPresence.OnGlobalUpdate) == "function" then
        if ChildDidWork(CustomUI.TargetPresence.OnGlobalUpdate(timePassed)) then
            didWork = true
        end
    end
    if type(CustomUI.TargetHUD) == "table"
        and type(CustomUI.TargetHUD.OnGlobalUpdate) == "function" then
        if ChildDidWork(CustomUI.TargetHUD.OnGlobalUpdate(timePassed)) then
            didWork = true
        end
    end
    if type(CustomUI.SmartAssist) == "table"
        and type(CustomUI.SmartAssist.OnUpdate) == "function" then
        if ChildDidWork(CustomUI.SmartAssist.OnUpdate(timePassed)) then
            didWork = true
        end
    end
    if type(CustomUI.TargetWindow) == "table"
        and type(CustomUI.TargetWindow.TryPendingStockRehook) == "function" then
        if ChildDidWork(CustomUI.TargetWindow.TryPendingStockRehook()) then
            didWork = true
        end
    end
    if type(CustomUI.TargetWindow) == "table"
        and type(CustomUI.TargetWindow.OnGlobalUpdate) == "function" then
        if ChildDidWork(CustomUI.TargetWindow.OnGlobalUpdate(timePassed)) then
            didWork = true
        end
    end
    if type(CustomUI.PlayerStatusWindow) == "table"
        and type(CustomUI.PlayerStatusWindow.TryPendingStockRehook) == "function" then
        if ChildDidWork(CustomUI.PlayerStatusWindow.TryPendingStockRehook()) then
            didWork = true
        end
    end
    if type(CustomUI.PlayerPetWindow) == "table"
        and type(CustomUI.PlayerPetWindow.OnGlobalUpdate) == "function" then
        if ChildDidWork(CustomUI.PlayerPetWindow.OnGlobalUpdate(timePassed)) then
            didWork = true
        end
    end
    if didWork then
        CustomUI.Perf.Mark("CUI.Global")
    end
end

local function HookTargetInfo()
    if type(TargetInfo) ~= "table" or type(TargetInfo.UpdateFromClient) ~= "function" or originalUpdateFromClient then
        return
    end

    originalUpdateFromClient = TargetInfo.UpdateFromClient
    g_updateFromClientWrapper = function(self)
        if CustomUI.TargetUpdateFlag then
            return
        end

        local targets = GetUpdatedTargets()
        if targets ~= nil then
            CustomUI.Perf.Begin("CUI.TargetInfo")
            for unitId, targetData in pairs(targets) do
                TargetInfo:SetUnitInfo(unitId, targetData)
            end
            if type(CustomUI.TargetPresence) == "table"
                and type(CustomUI.TargetPresence.OnCacheBatch) == "function" then
                CustomUI.TargetPresence.OnCacheBatch(targets)
            end
            CustomUI.Perf.End("CUI.TargetInfo")
        end
        -- Do not ClearUnits() when GetUpdatedTargets() is nil (batch already consumed).
        -- A spurious second UpdateFromClient() was wiping the cache and flickering target UI.

        CustomUI.TargetUpdateFlag = true
    end
    TargetInfo.UpdateFromClient = g_updateFromClientWrapper
end

local function UnhookTargetInfo()
    if originalUpdateFromClient == nil then
        return
    end
    -- Only restore if our wrapper is still installed (FollowLeader pattern; #22).
    if type(TargetInfo) == "table" and TargetInfo.UpdateFromClient == g_updateFromClientWrapper then
        TargetInfo.UpdateFromClient = originalUpdateFromClient
    end
    g_updateFromClientWrapper = nil
    originalUpdateFromClient = nil
end

local function EnsureRootWindowInstances()
    if type(CreateWindow) ~= "function" then
        return
    end

    for i = 1, #ROOT_WINDOW_NAMES do
        local w = ROOT_WINDOW_NAMES[i]
        if type(DoesWindowExist) ~= "function" or not DoesWindowExist(w) then
            CreateWindow(w, w == "CustomUIGlobalUpdateDriver")
        end
    end
end

function CustomUI.Initialize()
    if CustomUI.State.initialized then
        return
    end

    HookTargetInfo()
    EnsureRootWindowInstances()

    CustomUI.State.initialized = true
    CustomUI.State.loadCount = CustomUI.State.loadCount + 1
    CustomUI.State.slashRegistered = false
    CustomUI.Settings.version = CustomUI.Version

    CustomUI.RegisterSlashCommands()
    CustomUI.InstallChatLinkHook()
    CustomUI.RegisterFollowLeaderHandlers()
    CustomUI.RefreshFollowLeaderMacro()
    CustomUI.InitializeComponents()
    if type(CustomUI.TargetRenownLookup) == "table"
        and type(CustomUI.TargetRenownLookup.InstallMouseOverHook) == "function"
    then
        CustomUI.TargetRenownLookup.InstallMouseOverHook()
    end
    if type(CustomUI.SmartAssist) == "table" and type(CustomUI.SmartAssist.Initialize) == "function" then
        CustomUI.SmartAssist.Initialize()
    end
    CustomUI.PrintStatusMessage()
end

function CustomUI.Shutdown()
    if not CustomUI.State.initialized then
        return
    end

    CustomUI.UnregisterSlashCommands()
    CustomUI.UninstallChatLinkHook()
    CustomUI.UnregisterFollowLeaderHandlers()
    if type(CustomUI.SmartAssist) == "table" and type(CustomUI.SmartAssist.Shutdown) == "function" then
        CustomUI.SmartAssist.Shutdown()
    end
    CustomUI.ShutdownComponents()
    UnhookTargetInfo()

    CustomUI.State.initialized = false
end

