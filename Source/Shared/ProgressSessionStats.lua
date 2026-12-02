----------------------------------------------------------------
-- CustomUI.ProgressSessionStats
-- Session XP / Renown gained + per-hour rates for PlayerStatus
-- Rank and Renown badge tooltips. RAM-only; resets on /reload.
----------------------------------------------------------------

if not CustomUI then
    CustomUI = {}
end

CustomUI.ProgressSessionStats = CustomUI.ProgressSessionStats or {}

local Stats = CustomUI.ProgressSessionStats

local c_MIN_RATE_SECONDS = 60

local m_armed = false
local m_sessionStart = 0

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

--- Apply a positive-only earned delta; ignore bar resets on rank-up.
local function ApplySample(bucket, earned, needed, rank)
    earned = tonumber(earned)
    needed = tonumber(needed)
    rank = tonumber(rank)

    if bucket.lastEarned == nil then
        bucket.lastEarned = earned or 0
        bucket.lastNeeded = needed
        bucket.lastRank = rank
        return
    end

    local rankChanged = rank ~= nil and bucket.lastRank ~= nil and rank ~= bucket.lastRank
    local neededChanged = needed ~= nil and bucket.lastNeeded ~= nil and needed ~= bucket.lastNeeded

    if rankChanged or neededChanged then
        -- Level / renown rank-up resets the bar; do not subtract.
        bucket.lastEarned = earned or 0
        bucket.lastNeeded = needed
        bucket.lastRank = rank
        return
    end

    if earned ~= nil and earned > bucket.lastEarned then
        bucket.sessionGained = bucket.sessionGained + (earned - bucket.lastEarned)
    end

    if earned ~= nil then
        bucket.lastEarned = earned
    end
    if needed ~= nil then
        bucket.lastNeeded = needed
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

local function SnapshotRates(bucket)
    local gained = math.floor(tonumber(bucket.sessionGained) or 0)
    if gained < 0 then
        gained = 0
    end
    local elapsed = NowSeconds() - (tonumber(m_sessionStart) or 0)
    if elapsed < 0 then
        elapsed = 0
    end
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

function Stats.Reset()
    m_sessionStart = NowSeconds()
    m_xp.sessionGained = 0
    m_xp.lastEarned = nil
    m_xp.lastNeeded = nil
    m_xp.lastRank = nil
    m_rp.sessionGained = 0
    m_rp.lastEarned = nil
    m_rp.lastNeeded = nil
    m_rp.lastRank = nil

    local xe, xn, xr = ReadXpSample()
    if xe ~= nil then
        ApplySample(m_xp, xe, xn, xr)
    end
    local re, rn, rr = ReadRpSample()
    if re ~= nil then
        ApplySample(m_rp, re, rn, rr)
    end
end

function Stats.Arm()
    Stats.Reset()
    m_armed = true
end

function Stats.Disarm()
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
    ApplySample(m_xp, earned, needed, rank)
end

function Stats.OnRenownUpdated()
    if not m_armed then
        return
    end
    local earned, needed, rank = ReadRpSample()
    if earned == nil then
        return
    end
    ApplySample(m_rp, earned, needed, rank)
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
