-- Run from the repo root: lua tests/auto_potion.lua (Lua 5.1).
-- Exercise the real event handlers with a fake clock, backpack and item sink.
local file = "Source/Components/QoL/Controller/QoLAutoPotion.lua"
local f = assert(io.open(file, "r"))
local source = f:read("*a"):gsub('%f[%a]L"', '"') -- WAR wide string literals
f:close()
local loadAddon = assert(loadstring(source, "@" .. file))
local ap, player, settings, bag, sent, reads, hotbar, buffs
local function noop() end
function DoesWindowExist() return false end
function GetBuffs() return buffs end
function GetInventoryItemData()
	reads = reads + 1
	return bag
end
function GetHotbarCooldown() return hotbar, 1.5 end
function SendUseItem(loc, slot)
	assert(loc == 2)
	sent[#sent + 1] = slot
end
function GetComputerTime() return 86399 end
towstring = tostring

local function item(uid, name, ref, cd)
	return { uniqueID = uid, name = name, stackCount = 3, iLevel = 40, type = 31,
		bonus = { { type = 3, reference = ref, cooldownTimeLeft = cd or 0 } } }
end
local function reset()
	player = { worldObjNum = 42, inCombat = true, isInScenario = true, level = 40,
		hitPoints = { current = 10000, maximum = 10000 },
		actionPoints = { current = 300, maximum = 300 } }
	GameData = { Player = player, ItemLocs = { INVENTORY = 2 }, BuffTargetType = { SELF = 1 },
		CombatEvent = { HIT = 1 }, ChatData = { type = 7 } }
	SystemData = { ChatLogFilters = { ABILITY_ERROR = 7 } }
	settings = { enabled = true, combatOnly = true, useInRvr = true, screenAlert = false,
		decisionLog = true }
	CustomUI = { QoL = { EnsureSettings = function() return { autoPotion = settings } end },
		Perf = { Begin = noop, End = noop } }
	bag = {
		item(3000209, "Draught of Recovery", 7872),
		item(3000049, "Lasting Elixir of Recovery", 7883),
		item(3000409, "Rejuvenating Draught", 34015),
	}
	sent, reads, hotbar, buffs = {}, 0, 0, {}
	loadAddon()
	ap = CustomUI.QoL.AutoPotion
	ap.Enable()
end
local function hp(value, delta)
	player.hitPoints.current = value
	ap.OnHpUpdated()
	if delta then ap.OnCombatEvent(42, delta, 1, 123) end
end
local function action(value)
	player.actionPoints.current = value
	ap.OnApUpdated()
end
local function expect(slots, why)
	local actual = table.concat(sent, ",")
	assert(actual == slots, why .. ": expected [" .. slots .. "], got [" .. actual .. "]")
end

reset()
hp(8350, -1650)
ap.OnUpdate(0.1)
expect("", "do not spend a three-minute cooldown on chip damage")
assert(reads == 0, "no bag reads for chip damage")
hp(7200, -1150)
ap.OnUpdate(0.1)
expect("1", "fresh burst")
assert(reads == 1, "one bag snapshot per selection")

reset()
player.hitPoints.maximum = 8940
hp(7935, -1005)
ap.OnUpdate(0.01)
hp(7459, -476)
ap.OnUpdate(0.05)
expect("", "hold the shared heal cooldown at the observed shallow deficits")
ap.OnUpdate(30)
hp(3843, -3616)
ap.OnUpdate(0.01)
expect("1", "instant heal still available when HP falls to 43%")

reset()
ap.OnBeginCast(100)
hp(2100, -7900)
ap.OnUpdate(1)
hp(9800, 7700)
ap.OnUpdate(0.51)
expect("", "even a critical decision expires after recovery")
hp(3200, -6600)
ap.OnUpdate(0.01)
expect("1", "critical HP overrides an old heal")

reset()
hotbar = 0.04
action(20)
ap.OnUpdate(0.01)
expect("", "never fire at the GCD edge")
hp(2500)
hotbar = 0
ap.OnUpdate(0.05)
expect("1", "critical HP preempts AP at first clear frame")

reset()
action(30)
ap.OnBeginCast(100)
ap.OnUpdate(1)
action(180)
ap.OnUpdate(0.51)
expect("", "AP recovered during GCD")
action(75)
GameData.ChatData.text = "Not enough action points"
ap.OnChatTextArrived()
ap.OnUpdate(0.02)
expect("3", "recent low AP failure")
hp(2000)
ap.OnUpdate(1.51)
expect("3,1", "missed AP request must not blindly retry ahead of HP")

reset()
action(90)
GameData.ChatData.text = "Not enough AP"
ap.OnChatTextArrived()
ap.OnUpdate(0.01)
ap.OnUpdate(1.51)
expect("3,3", "recheck a rejected AP dose while the low-AP error is fresh")
ap.OnUpdate(3.1)
expect("3,3", "expired ability error does not justify another dose")

reset()
action(nil)
GameData.ChatData.text = "Not enough AP"
ap.OnChatTextArrived()
ap.OnUpdate(0.05)
expect("", "incomplete AP data is not an empty bar")
hp(2500)
ap.OnUpdate(0.01)
expect("1", "missing AP does not block healing")

reset()
local inventory = bag
bag = {}
hp(3000)
ap.OnUpdate(0.01)
expect("", "empty bag snapshot")
bag = inventory
ap.OnUpdate(0.11)
expect("1", "inventory recovers without a slot event")

reset()
hp(2500)
ap.OnUpdate(0.01)
bag[4] = bag[1]
bag[1] = item(99, "Potion of Power", 7901, 180)
ap.OnUpdate(1.51)
expect("1,4", "ignore unrelated cooldown and re-resolve moved stack")
ap.OnUpdate(1.51)
expect("1,4", "back off repeated misses")
ap.OnUpdate(3.01)
expect("1,4,4", "sub-second clock and bounded backoff work across ticks")

for reason, change in pairs({
	["combat ended"] = function() player.inCombat = false end,
	["RvR disabled"] = function() settings.useInRvr = false end,
	["rez illness"] = function() buffs[1] = { abilityId = 1497 }; ap.OnEffectsUpdated() end,
	["dead"] = function() player.isDead = true end,
	["healed"] = function() hp(9900) end,
	["disabled"] = function() settings.enabled = false; ap.Disable() end,
	["categories off"] = function() settings.useHeal = false; settings.useHot = false end,
}) do
	reset()
	hp(3000)
	ap.OnUpdate(0.01)
	change()
	ap.OnUpdate(1.51)
	ap.OnUpdate(3)
	expect("1", "no stale retry: " .. reason)
end

reset()
hp(6200, -800)
ap.OnUpdate(0.05)
expect("2", "sustained losses favor HoT")
bag[1].bonus[1].cooldownTimeLeft = 180
ap.OnUpdate(0.1)
bag[1].bonus[1].cooldownTimeLeft = 0
hp(3000)
ap.OnUpdate(1.5)
expect("2", "sibling cooldown confirms and locks the crafted family")
bag[4] = item(208299, "Currency heal", 7872)
ap.OnInventoryUpdated()
ap.OnUpdate(0.01)
expect("2,4", "independent heal family available in emergency")

reset()
bag[4] = item(208299, "Currency heal", 7872)
hp(6900, -3100)
ap.OnUpdate(0.05)
bag[1].bonus[1].cooldownTimeLeft = 180
ap.OnUpdate(0.1)
hp(9000)
ap.OnUpdate(1.5)
expect("1", "no cross-family combo after recovery")

reset()
bag[4] = item(208299, "Currency heal", 7872)
hp(6900, -3100)
ap.OnUpdate(0.05)
bag[1].bonus[1].cooldownTimeLeft = 180
ap.OnUpdate(0.1)
ap.OnUpdate(1.2)
hp(6800, -100)
ap.OnUpdate(0.3)
expect("1", "a small new hit must not reuse damage from before the dose")

reset()
hp(6300, -2100)
ap.OnCombatEvent(42, 2050, 1, 321)
ap.OnUpdate(0.1)
ap.OnUpdate(3.1)
expect("", "external heals cover pressure; no stale burst")
hp(5000)
ap.OnUpdate(0.01)
expect("1", "large quiet deficit still treated")

reset()
ap.OnBeginCast(245)
action(0)
ap.OnUpdate(1.6)
action(250)
ap.OnUpdate(0.5)
expect("", "Flee does not force a dose into recovered AP")
reset()
ap.OnBeginCast(245)
action(0)
hp(2200)
ap.OnUpdate(1.51)
expect("1", "Flee arming cannot block a heal")
reset()
settings.fleeOverride = false
ap.OnBeginCast(245)
action(95)
ap.OnUpdate(2.1)
expect("", "Flee override disabled")
reset()
ap.OnBeginCast(245)
action(95)
ap.OnUpdate(2.1)
expect("3", "Flee with low AP")

reset()
player.isInScenario = false
player.isInRvRLake = true
hp(2500)
ap.OnUpdate(0.1)
expect("1", "RvR lake context")

reset()
player.isInScenario = false
settings.useInPve = true
CustomUI.Archetypes = { HEAL = 2, GetArchetypeForCareerLine = function() return 2 end }
function GetGroupData() return { { careerLine = 1 } } end
hp(6800, -3200)
ap.OnUpdate(0.05)
expect("", "conserve with PvE healer")
hp(2800, -4000)
ap.OnUpdate(0.05)
expect("1", "PvE healer does not suppress emergency")

reset()
bag[4] = item(55, "Aversion", 81)
settings.useHeal, settings.useHot = false, false
hp(3500)
ap.OnUpdate(0.01)
expect("", "shield requires incoming hits")
hp(3400, -100)
ap.OnUpdate(0.01)
expect("4", "shield fallback with fresh incoming damage")

reset()
bag[1].bonus[1].cooldownTimeLeft = 120
hp(2500, -7500)
ap.OnUpdate(0.51)
expect("", "cooling instant blocks the shared HoT")
local log = ap.DebugSnapshot().recentLog
assert(log[#log]:find("HEAL_STANDARD:120", 1, true), "show the shared cooldown in the idle log")
bag[1].bonus[1].cooldownTimeLeft = 0
ap.OnUpdate(0.11)
expect("1", "cooldown clears without a fresh HP event")

reset()
ap.DebugQueueCdSelectProbe()
ap.OnUpdate(0.01)
assert(ap._lastCdSelectProbe:find("probe_critical", 1, true), ap._lastCdSelectProbe)
expect("", "debug selection must not drink")
print("AutoPotion checks passed")
