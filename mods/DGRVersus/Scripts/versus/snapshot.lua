-- Snapshot: what a new endless run took from the account's progress, so the guest's run can start from the host's.
-- Loading this file has no side effects; it returns the module table. Game thread only; Take and Apply belong
-- after Challenge.InMainGame() and before the first turn draws (the run start is held at the gate meanwhile).
--
--   Take()          one line "key=value;key=value..." (no tabs, so it travels as one message field)
--   Apply(s)        set this copy's run to it; true, or false and the first key it could not set
--   Diff(a, b)      "" when equal, else "key: a vs b; ..."
--
-- Which keys (docs/findings/random-points.md, "The start snapshot"): two accounts differ in the progress a run is
-- built from (level and round, coins, hand limit, souls, unlocked drinks and tricks, trick ranks, the starting
-- hand), in the acquired souls and key items whose bonuses the run reads all along (hand limit, free rule changes,
-- alcohol max) and in what the start derived from it (the drink options, both drinkers' alcohol). Progress values
-- and key items are written as properties (no delegates fire); souls and derived values through the game's setters.

local Force = require("versus.force")

local Snapshot = {}

local SKILL_ASSET = "/Game/Bacchus/Gameplay/MainGame/SkillItem/DA_SkillItemV2_%04d.DA_SkillItemV2_%04d"
local DRINK_ASSET = "/Game/Bacchus/Gameplay/MainGame/Drink/DA_Drink_%04d.DA_Drink_%04d"

local function Valid(o) return o ~= nil and o:IsValid() end
local function Progress() return FindFirstOf("BCS_PlayerProgressSubsystem") end
local function Main() return FindFirstOf("BCS_MainGameSubsystem") end
local function Souls() return FindFirstOf("BCS_SoulSubsystem") end

local function OwnedKeys()
    local keys = {}
    Souls().OwnedKeyItemIDs:ForEach(function(_, e) keys[#keys + 1] = e:get():ToString() end)
    table.sort(keys)
    return keys
end

local function Asset(pattern, id)
    local a = StaticFindObject(string.format(pattern, id, id))
    if not Valid(a) then error("no asset for id " .. tostring(id)) end
    return a
end

local function Ids(s)
    local ids = {}
    for id in s:gmatch("%d+") do ids[#ids + 1] = tonumber(id) end
    return ids
end

local function IdList(array, field)
    local ids = {}
    array:ForEach(function(_, e) ids[#ids + 1] = tostring(e:get()[field]) end)
    return table.concat(ids, ",")
end

local function SetIdList(array, ids, pattern)
    local assets = {}
    for _, id in ipairs(Ids(ids)) do assets[#assets + 1] = Asset(pattern, id) end
    array:Empty()
    for i, a in ipairs(assets) do array[i] = a end
end

-- A PlayerProgressSubsystem integer, written as a property.
local function ProgressInt(name)
    return {
        get = function() return tostring(Progress()[name]) end,
        set = function(v) Progress()[name] = tonumber(v) end,
    }
end

local function Drinker(who)
    return Main()[who].DrinkerStatus
end

-- "current/max" of a drinker's alcohol.
local function Alcohol(who)
    return {
        get = function()
            local s = Drinker(who)
            return s.AlcoholCurrent .. "/" .. s.AlcoholMax
        end,
        set = function(v)
            local current, max = v:match("^(%-?%d+)/(%-?%d+)$")
            local s = Drinker(who)
            s:SetAlcoholMax(tonumber(max))
            s:SetCurrentAlcohol(tonumber(current), false)
        end,
    }
end

-- In the order Apply sets them: souls and key items first (a change makes the game recompute bonuses into the
-- progress), then progress, what the start derived from it last.
local FIELDS = {
    -- "SoulID:count" in id order
    { "souls", {
        get = function()
            local souls = {}
            Souls().AcquiredSoulCounts:ForEach(function(k, v) souls[#souls + 1] = k:get():ToString() .. ":" .. v:get() end)
            table.sort(souls)
            return table.concat(souls, ",")
        end,
        set = function(v)
            local s = Souls()
            s:DebugClearAll() -- drops the key items too; "keys" comes next
            for id, count in v:gmatch("([^:,]+):(%d+)") do s:DebugSetSoulAcquiredCount(FName(id), tonumber(count)) end
        end,
    } },
    -- written as a property: GrantKeyItem does nothing while the run is still starting
    { "keys", {
        get = function() return table.concat(OwnedKeys(), ",") end,
        set = function(v)
            local owned = Souls().OwnedKeyItemIDs
            owned:Empty()
            for id in v:gmatch("[^,]+") do owned[#owned + 1] = FName(id) end
        end,
    } },
    { "level", ProgressInt("CurrentGameLevel") },
    { "round", ProgressInt("CurrentRound") },
    { "cleared", ProgressInt("ClearedRound") },
    { "levelWins", ProgressInt("CurrentLevelWinCount") },
    { "lp", ProgressInt("CurrentLP") },
    { "maxLp", ProgressInt("CurrentMaxLP") },
    { "playerLevel", ProgressInt("CurrentPlayerLevel") },
    { "runAlcohol", ProgressInt("CurrentRunAlcoholConsumed") },
    { "alcoholMax", ProgressInt("CurrentAlcoholMax") },
    { "alcoholBonus", ProgressInt("PersistentAlcoholMaxBonus") },
    { "handLimit", ProgressInt("BaseHandLimit") },
    { "initialTricks", ProgressInt("InitialActiveTrickCount") },
    { "soulCapacity", ProgressInt("CurrentSoulCapacity") },
    { "soulVariety", ProgressInt("CurrentSoulVariety") },
    { "coins", {
        get = function() return tostring(Progress():GetCoin()) end,
        set = function(v) Progress():SetCoin(tonumber(v)) end,
    } },
    { "unlockedTricks", {
        get = function() return IdList(Progress().UnlockedSkillItems, "SkillItemID") end,
        set = function(v) SetIdList(Progress().UnlockedSkillItems, v, SKILL_ASSET) end,
    } },
    { "unlockedDrinks", {
        get = function() return IdList(Progress().UnlockedDrinks, "DrinkID") end,
        set = function(v) SetIdList(Progress().UnlockedDrinks, v, DRINK_ASSET) end,
    } },
    -- "id:rank" in id order; an id the other account has no rank for is ranked 0
    { "ranks", {
        get = function()
            local ranks = {}
            Progress().SkillItemRanks:ForEach(function(k, v)
                if v:get() ~= 0 then ranks[#ranks + 1] = { k:get(), v:get() } end
            end)
            table.sort(ranks, function(a, b) return a[1] < b[1] end)
            local parts = {}
            for _, r in ipairs(ranks) do parts[#parts + 1] = r[1] .. ":" .. r[2] end
            return table.concat(parts, ",")
        end,
        set = function(v)
            local p = Progress()
            local wanted = {}
            for id, rank in v:gmatch("(%d+):(%d+)") do wanted[tonumber(id)] = tonumber(rank) end
            local present = {}
            p.SkillItemRanks:ForEach(function(k) present[#present + 1] = k:get() end)
            for _, id in ipairs(present) do
                if wanted[id] == nil then p:SetSkillRank(id, 0) end
            end
            for id, rank in pairs(wanted) do p:SetSkillRank(id, rank) end
        end,
    } },
    { "hand", {
        get = function()
            local ids = {}
            for _, item in ipairs(Progress():GetCurrentSkillItems()) do ids[#ids + 1] = tostring(item:get().SkillItemID) end
            return table.concat(ids, ",")
        end,
        set = function(v)
            local p = Progress()
            local assets = {}
            for _, id in ipairs(Ids(v)) do assets[#assets + 1] = Asset(SKILL_ASSET, id) end
            p:ClearCurrentSkillItems()
            for _, a in ipairs(assets) do p:AddCurrentSkillItemAllowOverLimit(a) end
        end,
    } },
    { "drinks", {
        get = function() return Force.DrinkOptions() end,
        set = function(v) if not Force.SetDrinkOptions(v) then error("drink options") end end,
    } },
    { "player", Alcohol("Player") },
    { "goddess", Alcohol("Bartender") },
}

local function Parse(s)
    local values = {}
    for key, value in s:gmatch("([^;=]+)=([^;]*)") do values[key] = value end
    return values
end

function Snapshot.Take()
    local parts = {}
    for _, f in ipairs(FIELDS) do parts[#parts + 1] = f[1] .. "=" .. f[2].get() end
    return table.concat(parts, ";")
end

function Snapshot.Apply(s)
    local values = Parse(s)
    for _, f in ipairs(FIELDS) do
        local key, field = f[1], f[2]
        if values[key] == nil then return false, key end
        local ok = pcall(field.set, values[key])
        if not ok then return false, key end
    end
    return true
end

function Snapshot.Diff(a, b)
    local va, vb = Parse(a), Parse(b)
    local parts = {}
    for _, f in ipairs(FIELDS) do
        local key = f[1]
        if va[key] ~= vb[key] then parts[#parts + 1] = key .. ": " .. tostring(va[key]) .. " vs " .. tostring(vb[key]) end
    end
    return table.concat(parts, "; ")
end

return Snapshot
