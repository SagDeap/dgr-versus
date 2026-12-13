-- Force: makes a copy's chance the same as another copy's. Loading this file has no side effects; it returns the
-- module table. Game thread only.
--
--   Install(session)   before every random point of a bout, seed the CRT's rand() (DGRNet.SeedRandom) with a
--                      number made of the session, the point and how many times that point has drawn; two copies
--                      installed with the same session that take the same steps draw the same
--   Uninstall()        remove the hooks and forget the counts and the history
--   Capture()          { deck = "DrinkID/Alcohol ...", board = { slot 1, 2, 3 = "DrinkID/n" }, famSkill = id|nil }
--   History()          what each random point drew since Install, in order ("deck 20/5 10/1 10/1", ...)
--   DrinkOptions()     the drinks a turn's deck is drawn from, as DrinkIDs ("20,80,90,10,60")
--   SetDrinkOptions(s) make them exactly these, in this order; a new run takes them from the player's progress, so
--                      two accounts start with different ones (the host's must be copied before the first turn)
--
-- How (docs/findings/random-points.md): the game draws its chance with rand() inside native functions that its
-- Blueprints call (SetupDrinkDeck, GlassPlacementHandler:Shuffle, SelectRandomFamSkillItem, ...) or with the
-- engine's Blueprint random nodes. A pre-hook runs on the game thread right before the native body, so a seed set
-- there decides that call's draws whatever else drew from rand() since (cosmetic timelines, other frames).

local Force = {}

local MAIN = "BCS_MainGameSubsystem"
local SLOTS = { "GetGlassLeft", "GetGlassCenter", "GetGlassRight" }

-- { UFunction path, point name, Lua function(self, params...) describing the draw after the call or nil }
local POINTS

local hooks = {}
local counts = {}
local history = {}

local function Valid(o) return o ~= nil and o:IsValid() end

local function Main()
    local m = FindFirstOf(MAIN)
    return Valid(m) and m or nil
end

local function Deck()
    local m = Main()
    if m == nil then return "" end
    local t = {}
    m.DrinkDeck:ForEach(function(_, e)
        local d = e:get()
        t[#t + 1] = string.format("%d/%d", d.DrinkID, d.Alcohol)
    end)
    return table.concat(t, " ")
end

-- Slot 1, 2, 3 = "DrinkID/n": n tells apart drinks of one type, counted from the board's lowest instance ID (each
-- copy numbers its drink instances on its own, so the IDs themselves differ between copies).
local function Board()
    local board = {}
    local m = Main()
    if m == nil or not Valid(m.GlassPlacementHandler) then return board end
    local drinks, low = {}, nil
    for slot, getter in ipairs(SLOTS) do
        local glass = m.GlassPlacementHandler[getter](m.GlassPlacementHandler)
        drinks[slot] = Valid(glass) and Valid(glass.DrinkData) and glass.DrinkData or nil
        if drinks[slot] and (low == nil or drinks[slot].ID < low) then low = drinks[slot].ID end
    end
    for slot = 1, #SLOTS do
        board[slot] = drinks[slot] and string.format("%d/%d", drinks[slot].DrinkID, drinks[slot].ID - low) or "-"
    end
    return board
end

local function FamSkill()
    local m = Main()
    if m == nil or not Valid(m.LastSuggestedFamSkill) then return nil end
    local partner = m.LastSuggestedFamSkillPartner
    return Valid(partner) and string.format("%d+%d", m.LastSuggestedFamSkill.SkillItemID, partner.SkillItemID)
        or tostring(m.LastSuggestedFamSkill.SkillItemID)
end

local DRINK_ASSET = "/Game/Bacchus/Gameplay/MainGame/Drink/DA_Drink_%04d.DA_Drink_%04d"

-- Options are kept per alcohol type; a seeded draw picks by index, so the order inside each list matters.
function Force.DrinkOptions()
    local m = Main()
    if m == nil then return "" end
    local ids = {}
    m.DrinkDeckOptionMap:ForEach(function(_, list)
        list:get().Drinks:ForEach(function(_, e) ids[#ids + 1] = tostring(e:get().DrinkID) end)
    end)
    return table.concat(ids, ",")
end

function Force.SetDrinkOptions(ids)
    local m = Main()
    if m == nil then return false end
    local assets = {}
    for id in ids:gmatch("%d+") do
        local asset = StaticFindObject(string.format(DRINK_ASSET, tonumber(id), tonumber(id)))
        if not Valid(asset) then return false end
        assets[#assets + 1] = asset
    end
    m.DrinkDeckOptionMap:ForEach(function(_, list) list:get().Drinks:Empty() end)
    -- the game files each drink under its alcohol type, keeping the order of the calls
    for _, asset in ipairs(assets) do m:AddDrinkToDeckOption(asset) end
    return true
end

function Force.Capture()
    return { deck = Deck(), board = Board(), famSkill = FamSkill() }
end

POINTS = {
    { "/Script/Bacchus.BCS_MainGameSubsystem:SetupDrinkDeck", "deck", function() return Deck() end },
    { "/Script/Bacchus.BCS_MainGameSubsystem:ShuffleDrinkDeck", "deckShuffle", function() return Deck() end },
    { "/Script/Bacchus.BCS_MainGameSubsystem:AddDrinkToDeckRandom", "deckReturn", function() return Deck() end },
    { "/Script/Bacchus.BCS_GlassPlacementHandler:Shuffle", "board", function() return table.concat(Board(), " ") end },
    { "/Script/Bacchus.BCS_MainGameSubsystem:SelectRandomFamSkillItem", "rule", function() return tostring(FamSkill()) end },
    -- a native post-hook gets (self, return value, params...)
    { "/Script/Bacchus.BCS_DrinkDataAsset:GetAdditionalSkillRandom", "draw", function(_, ret)
        local item = ret and ret:get()
        return Valid(item) and tostring(item.SkillItemID) or "none"
    end },
    -- Blueprint random nodes; their result is not reported. Not Array_Random / Array_Shuffle (the goddess AI's glass
    -- pick, cheers, voice variants): they are wildcard functions, and UE4SS's hook re-reads their parameters by the
    -- declared int32 types, so her pick gets no glass and the turn goes back to the player. The hook cannot be
    -- taken off again either (UnregisterHook keeps UE4SS's wrapper on the function until the game restarts).
    { "/Script/Engine.KismetMathLibrary:RandomInteger", "int" },
    { "/Script/Engine.KismetMathLibrary:RandomIntegerInRange", "intRange" },
    { "/Script/Engine.KismetMathLibrary:RandomBool", "bool" },
    { "/Script/Engine.KismetMathLibrary:RandomBoolWithWeight", "boolWeight" },
    { "/Script/Engine.KismetMathLibrary:RandomFloat", "float" },
    { "/Script/Engine.KismetMathLibrary:RandomFloatInRange", "floatRange" },
}

-- FNV-1a of the point name, so each point has its own seed sequence
local function Hash(s)
    local h = 0x811C9DC5
    for i = 1, #s do h = ((h ~ s:byte(i)) * 0x01000193) & 0xFFFFFFFF end
    return h
end

-- Right after srand(s), MSVC's rand() returns about s * 214013 >> 16, so seeds that differ by little draw nearly
-- the same first number; a 32-bit finalizer spreads consecutive counts over the whole range.
local function Seed(session, point, n)
    local h = (session * 1000003 + Hash(point) + n) & 0xFFFFFFFF
    h = ((h ~ (h >> 16)) * 0x7FEB352D) & 0xFFFFFFFF
    h = ((h ~ (h >> 15)) * 0x846CA68B) & 0xFFFFFFFF
    return h ~ (h >> 16)
end

function Force.Install(session)
    Force.Uninstall()
    for _, p in ipairs(POINTS) do
        local path, point, report = p[1], p[2], p[3]
        local pre = function()
            local n = (counts[point] or 0) + 1
            counts[point] = n
            DGRNet.SeedRandom(Seed(session, point, n))
        end
        local ok, preId, postId
        if report then
            ok, preId, postId = pcall(RegisterHook, path, pre, function(...)
                history[#history + 1] = point .. " " .. report(...)
            end)
        else
            ok, preId, postId = pcall(RegisterHook, path, pre)
        end
        if ok then hooks[#hooks + 1] = { path, preId, postId } end
    end
    return #hooks
end

function Force.Uninstall()
    for _, h in ipairs(hooks) do pcall(UnregisterHook, h[1], h[2], h[3]) end
    hooks, counts, history = {}, {}, {}
end

function Force.History()
    return history
end

return Force
