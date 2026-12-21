----------------------------------------------------------------
-- CustomUI.ProgressSessionStats
-- Session XP / Renown gained + per-hour rates for PlayerStatus
-- Rank and Renown badge tooltips.
--
-- Session boundary:
--   Clean LOG_OUT / EXIT_GAME -> drop this character's blob + ModulesSaveSettings
--     so the next login starts fresh.
--   Crash / kill -> no logout event, last flushed blob remains -> restore
--     unless wall-clock gap since lastSeenEpoch exceeds SESSION_GAP (stale).
--   /reload -> Persist + flush; same session continues.
-- GetEpochTime() is the wall clock (not GetGameTime, which resets on reload).
-- Crash gap: Arm writes baselines and session start. Mid-session XP/renown
-- updates stay in memory. On restore, ApplySample credits live bars against
-- those saved baselines. When that catch-up actually credits XP/RP, the clamped
-- wall-clock gap since lastSeen is added to elapsedBase so Per hour stays
-- accurate after a crash, including a crash after /reloadui.
-- ModulesSaveSettings walks every loaded module, so XP/renown must not call it.
----------------------------------------------------------------

if not CustomUI then
    CustomUI = {}
end

CustomUI.ProgressSessionStats = CustomUI.ProgressSessionStats or {}

local Stats = CustomUI.ProgressSessionStats

local c_MIN_RATE_SECONDS = 60
local c_SETTINGS_KEY = "ProgressSession"

local m_armed = false
local m_handlersRegistered = false
-- GetGameTime() resets on /reload, so keep accumulated elapsed in Settings.
local m_elapsedBase = 0
local m_segmentStart = 0
local m_characterKey = nil

local m_xp = {
    sessionGained = 0,
    lastEarned = nil,
    lastNeeded = nil,
    lastRank = nil,
}

local m_rp = {
    sessionGained = 0,
    lastEarned = nil,
    lastNeeded = nil,
    lastRank = nil,
}

local function NowSeconds()
    if type(GetGameTime) == "function" then
        local ok, value = pcall(GetGameTime)
        if ok and type(value) == "number" then
            return value
        end
    end
    return 0
end

local function FormatGroupedNumber(num)
    num = math.floor(tonumber(num) or 0)
    if num < 0 then
        num = 0
    end
    if num < 1000 then
        return towstring(num)
    end
    local parts = {}
    local n = num
    while n >= 1000 do
        parts[#parts + 1] = string.format("%03d", n % 1000)
        n = math.floor(n / 1000)
    end
    parts[#parts + 1] = tostring(n)
    local out = parts[#parts]
    for i = #parts - 1, 1, -1 do
        out = out .. "," .. parts[i]
    end
    return towstring(out)
end

local function CharacterKey()
    local name = GameData and GameData.Player and GameData.Player.name
    if name == nil then
        return nil
    end
    if type(name) == "wstring" and type(WStringsRemoveGrammar) == "function" then
        name = WStringsRemoveGrammar(name)
    end
    if type(name) == "wstring" and type(WStringToString) == "function" then
        name = WStringToString(name)
    end
    if type(name) ~= "string" then
        name = tostring(name)
    end
    name = name:gsub("%^.*$", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then
        return nil
    end
    return name
end

local c_SETTINGS_SCHEMA = 4

local function EnsureSettingsRoot()
    CustomUI.Settings = CustomUI.Settings or {}
    if type(CustomUI.Settings[c_SETTINGS_KEY]) ~= "table" then
        CustomUI.Settings[c_SETTINGS_KEY] = {}
    end
    local root = CustomUI.Settings[c_SETTINGS_KEY]
    -- v2: neededChanged inflation. v3: stub baseline. v4: crash restore rank-up double-count.
    if tonumber(root._schema) ~= c_SETTINGS_SCHEMA then
        for key in pairs(root) do
            root[key] = nil
        end
        root._schema = c_SETTINGS_SCHEMA
    end
    return root
end

local function ElapsedSeconds()
    local segment = NowSeconds() - (tonumber(m_segmentStart) or 0)
    if segment < 0 then
        segment = 0
    end
    local total = (tonumber(m_elapsedBase) or 0) + segment
    if total < 0 then
        total = 0
    end
    return total
end

local function FlushElapsedSegment()
    local segment = NowSeconds() - (tonumber(m_segmentStart) or 0)
    if segment > 0 then
        m_elapsedBase = (tonumber(m_elapsedBase) or 0) + segment
    end
    m_segmentStart = NowSeconds()
end

-- Reject stub samples (client often reports 0/0 or earned=0 before real bar data loads).
-- isRenown: renown never uses a real 0/0 maxed bar; XP at cap can be 0/0.
local function SampleReady(earned, needed, isRenown)
    earned = tonumber(earned)
    if earned == nil then
        return false
    end
    needed = tonumber(needed)
    if earned <= 0 and needed ~= nil and needed > 1000 then
        return false
    end
    if isRenown and earned <= 0 and (needed == nil or needed <= 0) then
        return false
    end
    return true
end

local function BaselineUsable(lastEarned, lastNeeded, lastRank, isRenown)
    lastEarned = tonumber(lastEarned)
    if lastEarned == nil then
        return false
    end
    lastRank = tonumber(lastRank)
    if isRenown and (lastRank == nil or lastRank <= 0) then
        return false
    end
    lastNeeded = tonumber(lastNeeded)
    if isRenown and lastEarned <= 0 and (lastNeeded == nil or lastNeeded <= 0) then
        return false
    end
    -- earned=0 with a real needed ceiling is a load stub — unusable for catch-up.
    if lastEarned <= 0 and lastNeeded ~= nil and lastNeeded > 1000 then
        return false
    end
    return true
end

--- Apply a positive-only earned delta.
--- Rank-up: credit remainder of the old bar + any progress already on the new bar.
--- Needed-only changes update the ceiling; they must NOT reset the baseline (that
--- caused Session to re-count climbs and inflate RP/XP totals).
local function ApplySample(bucket, earned, needed, rank, isRenown)
    earned = tonumber(earned)
    needed = tonumber(needed)
    rank = tonumber(rank)
    isRenown = isRenown == true

    if not SampleReady(earned, needed, isRenown) then
        return
    end

    if bucket.lastEarned == nil then
        bucket.lastEarned = earned or 0
        bucket.lastNeeded = needed
        bucket.lastRank = rank
        return
    end

    local rankChanged = rank ~= nil and bucket.lastRank ~= nil and rank ~= bucket.lastRank

    if rankChanged then
        local prevEarned = tonumber(bucket.lastEarned) or 0
        local prevNeeded = tonumber(bucket.lastNeeded)
        -- Ignore stub->real transitions disguised as rank changes (0/nil needed blips).
        -- Crash restore never ApplySamples across a rank change (see TryRestore).
        if prevEarned <= 0 and (prevNeeded == nil or prevNeeded <= 1000) then
            bucket.lastEarned = earned or 0
            bucket.lastNeeded = needed
            bucket.lastRank = rank
            return
        end
        if prevNeeded ~= nil and prevNeeded > prevEarned then
            bucket.sessionGained = bucket.sessionGained + (prevNeeded - prevEarned)
        end
        if earned ~= nil and earned > 0 then
            bucket.sessionGained = bucket.sessionGained + earned
        end
        bucket.lastEarned = earned or 0
        bucket.lastNeeded = needed
        bucket.lastRank = rank
        return
    end

    if needed ~= nil then
        bucket.lastNeeded = needed
    end

    if earned ~= nil then
        if earned > bucket.lastEarned then
            local prev = tonumber(bucket.lastEarned) or 0
            local delta = earned - prev
            -- Stub baseline (0) then real bar: resync only, do not credit the whole bar.
            local stubJump = prev <= 0 and delta >= 1000
            local almostFullBar = needed ~= nil
                and needed > 1000
                and delta >= (needed * 0.90)
                and prev <= (needed * 0.05)
            if not stubJump and not almostFullBar then
                bucket.sessionGained = bucket.sessionGained + delta
            end
        end
        -- Drop without rank change (blip / rewind): resync baseline only.
        bucket.lastEarned = earned
    end

    if rank ~= nil then
        bucket.lastRank = rank
    end
end

local function ReadXpSample()
    local p = GameData and GameData.Player
    local exp = p and p.Experience
    if exp == nil then
        return nil, nil, nil
    end
    return tonumber(exp.curXpEarned), tonumber(exp.curXpNeeded), tonumber(p.level)
end

local function ReadRpSample()
    local p = GameData and GameData.Player
    local renown = p and p.Renown
    if renown == nil then
        return nil, nil, nil
    end
    return tonumber(renown.curRenownEarned), tonumber(renown.curRenownNeeded), tonumber(renown.curRank)
end

local function SeedLiveSnapshots()
    m_xp.lastEarned = nil
    m_xp.lastNeeded = nil
    m_xp.lastRank = nil
    m_rp.lastEarned = nil
    m_rp.lastNeeded = nil
    m_rp.lastRank = nil

    local xe, xn, xr = ReadXpSample()
    if xe ~= nil then
        ApplySample(m_xp, xe, xn, xr, false)
    end
    local re, rn, rr = ReadRpSample()
    if re ~= nil then
        ApplySample(m_rp, re, rn, rr, true)
    end
end

local function SnapshotRates(bucket)
    local gained = math.floor(tonumber(bucket.sessionGained) or 0)
    if gained < 0 then
        gained = 0
    end
    local elapsed = ElapsedSeconds()
    local perHour = nil
    if elapsed >= c_MIN_RATE_SECONDS then
        local hours = elapsed / 3600
        if hours < (1 / 60) then
            hours = 1 / 60
        end
        perHour = math.floor(gained / hours)
    end
    return gained, perHour
end

-- Arm writes lastSeenEpoch. Mid-session updates do not flush to disk, so the
-- crash window has to cover a long play session. Next-day login is still stale.
local c_SESSION_GAP_SECONDS = 8 * 60 * 60

local function WallClockSeconds()
    if type(GetEpochTime) == "function" then
        local ok, value = pcall(GetEpochTime)
        if ok and type(value) == "number" then
            return value
        end
    end
    return nil
end

local function FlushSettingsToDisk()
    if type(ModulesSaveSettings) ~= "function" then
        return false
    end
    pcall(ModulesSaveSettings)
    return true
end

--- Drop only this character's session blob (keep schema + other characters).
local function ClearPersistedForCharacter(key)
    key = key or m_characterKey or CharacterKey()
    if key == nil then
        return
    end
    local root = EnsureSettingsRoot()
    root[key] = nil
end

function Stats.Persist()
    local key = m_characterKey or CharacterKey()
    if key == nil then
        return false
    end
    if m_armed then
        FlushElapsedSegment()
    end
    local root = EnsureSettingsRoot()
    local wall = WallClockSeconds()
    root[key] = {
        xpGained = math.floor(tonumber(m_xp.sessionGained) or 0),
        rpGained = math.floor(tonumber(m_rp.sessionGained) or 0),
        elapsedBase = math.floor(tonumber(m_elapsedBase) or 0),
        -- active=true means "not cleanly ended"; crash leaves this on disk.
        active = true,
        lastSeenEpoch = wall,
        -- Baselines for crash recovery (credit live - saved on next Arm).
        xpLastEarned = tonumber(m_xp.lastEarned),
        xpLastNeeded = tonumber(m_xp.lastNeeded),
        xpLastRank = tonumber(m_xp.lastRank),
        rpLastEarned = tonumber(m_rp.lastEarned),
        rpLastNeeded = tonumber(m_rp.lastNeeded),
        rpLastRank = tonumber(m_rp.lastRank),
    }
    m_characterKey = key
    return true
end

local function PersistAndMaybeFlushDisk(forceDisk)
    if not Stats.Persist() then
        return
    end
    if forceDisk then
        FlushSettingsToDisk()
    end
end

local function TryRestore()
    local key = CharacterKey()
    if key == nil then
        return false
    end
    local root = EnsureSettingsRoot()
    local saved = root[key]
    if type(saved) ~= "table" then
        return false
    end
    -- Clean logout clears the blob. If a blob remains, this is reload or crash
    -- recovery (active may be missing on pre-flag saves — treat as active).
    if saved.active == false then
        root[key] = nil
        return false
    end
    local lastSeen = tonumber(saved.lastSeenEpoch)
    local wall = WallClockSeconds()
    if lastSeen ~= nil and wall ~= nil then
        local gap = wall - lastSeen
        -- Clock skew / reboot: negative gap still continues (treat as fresh stamp).
        if gap > c_SESSION_GAP_SECONDS then
            root[key] = nil
            return false
        end
    end
    local xpGained = tonumber(saved.xpGained) or 0
    local rpGained = tonumber(saved.rpGained) or 0
    local elapsedBase = tonumber(saved.elapsedBase) or 0
    if xpGained < 0 then xpGained = 0 end
    if rpGained < 0 then rpGained = 0 end
    if elapsedBase < 0 then elapsedBase = 0 end
    -- Empty save is still a restore (session continued with zeros after reload).
    m_characterKey = key
    m_xp.sessionGained = xpGained
    m_rp.sessionGained = rpGained
    m_elapsedBase = elapsedBase
    m_segmentStart = NowSeconds()

    -- Crash catch-up: only credit earned delta when rank is unchanged.
    -- Rank-up across a crash must NOT re-ApplySample remainder — disk sessionGained
    -- may already include it, and stub baselines credit a full prior bar.
    local hasXpBase = BaselineUsable(saved.xpLastEarned, saved.xpLastNeeded, saved.xpLastRank, false)
    local hasRpBase = BaselineUsable(saved.rpLastEarned, saved.rpLastNeeded, saved.rpLastRank, true)
    if hasXpBase then
        m_xp.lastEarned = tonumber(saved.xpLastEarned) or 0
        m_xp.lastNeeded = tonumber(saved.xpLastNeeded)
        m_xp.lastRank = tonumber(saved.xpLastRank)
    else
        m_xp.lastEarned = nil
        m_xp.lastNeeded = nil
        m_xp.lastRank = nil
    end
    if hasRpBase then
        m_rp.lastEarned = tonumber(saved.rpLastEarned) or 0
        m_rp.lastNeeded = tonumber(saved.rpLastNeeded)
        m_rp.lastRank = tonumber(saved.rpLastRank)
    else
        m_rp.lastEarned = nil
        m_rp.lastNeeded = nil
        m_rp.lastRank = nil
    end

    local xe, xn, xr = ReadXpSample()
    if xe ~= nil then
        if hasXpBase and tonumber(saved.xpLastRank) ~= nil and xr ~= nil and xr ~= tonumber(saved.xpLastRank) then
            -- Rank-up across a crash: adopt the live bar, but ignore load-time stubs
            -- (earned=0, rank=0, needed>1000) so they cannot replace a valid baseline.
            if SampleReady(xe, xn, false) then
                m_xp.lastEarned = xe
                m_xp.lastNeeded = xn
                m_xp.lastRank = xr
            end
        else
            ApplySample(m_xp, xe, xn, xr, false)
        end
    end
    local re, rn, rr = ReadRpSample()
    if re ~= nil then
        if hasRpBase and tonumber(saved.rpLastRank) ~= nil and rr ~= nil and rr ~= tonumber(saved.rpLastRank) then
            if SampleReady(re, rn, true) then
                m_rp.lastEarned = re
                m_rp.lastNeeded = rn
                m_rp.lastRank = rr
            end
        else
            ApplySample(m_rp, re, rn, rr, true)
        end
    end

    -- Persist writes elapsedBase and lastSeen together. Mid-session updates
    -- stay in memory, so a crash leaves the last flushed snapshot on disk.
    -- Only add the clamped wall-clock gap when ApplySample actually credited
    -- catch-up XP/RP. That keeps Per hour accurate after a crash, including a
    -- crash after /reloadui, and avoids diluting rates when nothing was credited.
    -- A normal /reloadui with no catch-up credit leaves elapsedBase unchanged.
    local catchUpGained = (m_xp.sessionGained > xpGained) or (m_rp.sessionGained > rpGained)
    if catchUpGained and lastSeen ~= nil and wall ~= nil then
        local estimated = wall - lastSeen
        if estimated < 0 then
            estimated = 0
        elseif estimated > c_SESSION_GAP_SECONDS then
            estimated = c_SESSION_GAP_SECONDS
        end
        if estimated > 0 then
            m_elapsedBase = elapsedBase + estimated
        end
    end
    return true
end

function Stats.Reset()
    m_characterKey = CharacterKey()
    m_elapsedBase = 0
    m_segmentStart = NowSeconds()
    m_xp.sessionGained = 0
    m_rp.sessionGained = 0
    SeedLiveSnapshots()
end

local function EnsureHandlers()
    if m_handlersRegistered then
        return
    end
    local e = SystemData and SystemData.Events
    if type(e) ~= "table" or type(RegisterEventHandler) ~= "function" then
        return
    end
    if e.LOG_OUT then
        RegisterEventHandler(e.LOG_OUT, "CustomUI.ProgressSessionStats.OnLogOut")
    end
    if e.EXIT_GAME then
        RegisterEventHandler(e.EXIT_GAME, "CustomUI.ProgressSessionStats.OnLogOut")
    end
    if e.RELOAD_INTERFACE then
        RegisterEventHandler(e.RELOAD_INTERFACE, "CustomUI.ProgressSessionStats.OnReloadInterface")
    end
    m_handlersRegistered = true
end

function Stats.Arm()
    EnsureHandlers()
    if not TryRestore() then
        Stats.Reset()
    end
    m_armed = true
    -- Mark active on disk so a crash before the next logout restores this session.
    PersistAndMaybeFlushDisk(true)
end

function Stats.Disarm()
    if m_armed then
        PersistAndMaybeFlushDisk(true)
    end
    m_armed = false
end

function Stats.IsArmed()
    return m_armed == true
end

function Stats.OnXpUpdated()
    if not m_armed then
        return
    end
    local earned, needed, rank = ReadXpSample()
    if earned == nil then
        return
    end
    ApplySample(m_xp, earned, needed, rank, false)
    PersistAndMaybeFlushDisk(false)
end

function Stats.OnRenownUpdated()
    if not m_armed then
        return
    end
    local earned, needed, rank = ReadRpSample()
    if earned == nil then
        return
    end
    ApplySample(m_rp, earned, needed, rank, true)
    PersistAndMaybeFlushDisk(false)
end

--- Flush before /reload so Settings write includes current totals + elapsed.
function Stats.OnReloadInterface()
    if m_armed or m_characterKey ~= nil then
        PersistAndMaybeFlushDisk(true)
    end
end

--- True logout / exit: drop this character's session and force disk write so the
--- next login cannot mistake a clean end for crash recovery.
function Stats.OnLogOut()
    local key = m_characterKey or CharacterKey()
    ClearPersistedForCharacter(key)
    m_armed = false
    m_characterKey = nil
    m_elapsedBase = 0
    m_segmentStart = 0
    m_xp.sessionGained = 0
    m_rp.sessionGained = 0
    m_xp.lastEarned = nil
    m_xp.lastNeeded = nil
    m_xp.lastRank = nil
    m_rp.lastEarned = nil
    m_rp.lastNeeded = nil
    m_rp.lastRank = nil
    FlushSettingsToDisk()
end

--- Returns sessionGained (number), perHour (number or nil when too early).
function Stats.GetXpRates()
    return SnapshotRates(m_xp)
end

--- Returns sessionGained (number), perHour (number or nil when too early).
function Stats.GetRpRates()
    return SnapshotRates(m_rp)
end

function Stats.FormatGroupedNumber(num)
    return FormatGroupedNumber(num)
end

--- Append "Session:" / "Per hour:" lines starting at `line`. Returns next free line.
function Stats.AppendTooltipLines(line, sessionGained, perHour)
    line = tonumber(line) or 1
    sessionGained = math.floor(tonumber(sessionGained) or 0)
    if sessionGained < 0 then
        sessionGained = 0
    end

    Tooltips.SetTooltipText(line, 1, L"Session: " .. FormatGroupedNumber(sessionGained))
    Tooltips.SetTooltipColorDef(line, 1, Tooltips.COLOR_HEADING)
    line = line + 1

    local rateText
    if perHour == nil then
        rateText = L"--"
    else
        rateText = FormatGroupedNumber(perHour)
    end
    Tooltips.SetTooltipText(line, 1, L"Per hour: " .. rateText)
    Tooltips.SetTooltipColorDef(line, 1, Tooltips.COLOR_HEADING)
    return line + 1
end
